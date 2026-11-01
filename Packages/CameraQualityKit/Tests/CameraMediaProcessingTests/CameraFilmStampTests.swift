import CoreGraphics
import CoreImage
import ImageIO
import XCTest
@testable import CameraMediaProcessing
import CameraLUTCore
import CameraLUTRender

/// STAMP1101: the stamp sits in the lower-left corner, scales with the picture, and leaves the rest
/// of the photo untouched.
final class CameraFilmStampTests: XCTestCase {
    func testDateTextIsEnglishMonthDayYearAndTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "ko_KR")
        let date = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 9, minute: 5))!
        XCTAssertEqual(CameraFilmStamp.dateText(date, calendar: calendar), "November 1, 2026  09:05")
    }

    func testStampLightsOnlyTheLowerLeftCorner() throws {
        let canvas = CGRect(x: 0, y: 0, width: 1200, height: 900)
        let grey = CIImage(color: CIColor(red: 0.3, green: 0.3, blue: 0.3)).cropped(to: canvas)
        let stamped = CameraFilmStampRenderer.apply(
            CameraFilmStamp(date: Date(), cameraLine: "iPhone 18 Pro Max  24mm  f/1.8", placeLine: "Seongsu-dong, Seoul"),
            to: grey)
        let corner = try maximumRed(stamped, in: CGRect(x: 0, y: 0, width: 600, height: 200))
        let elsewhere = try maximumRed(stamped, in: CGRect(x: 700, y: 400, width: 400, height: 400))
        XCTAssertGreaterThan(corner, 0.6, "orange digits must appear bottom-left")
        XCTAssertEqual(elsewhere, 0.3, accuracy: 0.02)
        XCTAssertEqual(CameraFilmStampRenderer.apply(CameraFilmStamp(), to: grey).extent, canvas)
    }

    /// STAMPBG1101 / STAMPGRID1101: a stored-sideways photo (orientation tag 6) keeps its tag and
    /// pixel grid; the stamp lands in the lower-left corner of the upright picture.
    func testEncodedStampKeepsOrientationAndLandsLowerLeftUpright() throws {
        let stored = CIImage(color: CIColor(red: 0.3, green: 0.3, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 1600, height: 1200))
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let cg = try XCTUnwrap(CIContext().createCGImage(stored, from: stored.extent, format: .RGBA8, colorSpace: space))
        let encoded = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(encoded, "public.heic" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, cg, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let fields = CameraFilmStampEncoder.fields(date: Date(), camera: false, place: "Seoul")
        let stamped = try XCTUnwrap(CameraFilmStampEncoder.stamped(encoded as Data, fields: fields))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(stamped as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(properties[kCGImagePropertyOrientation] as? Int, 6)
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 1600)

        let upright = try XCTUnwrap(CIImage(data: stamped, options: [.applyOrientationProperty: true]))
        XCTAssertEqual(upright.extent.width, 1200)
        let e = upright.extent
        let lowerLeft = try maximumRed(upright, in: CGRect(x: e.minX, y: e.minY, width: 500, height: 150))
        let upperRight = try maximumRed(upright, in: CGRect(x: e.maxX - 500, y: e.maxY - 150, width: 500, height: 150))
        XCTAssertGreaterThan(lowerLeft, 0.6)
        XCTAssertLessThan(upperRight, 0.4)
        XCTAssertNil(CameraFilmStampEncoder.stamped(encoded as Data, fields: [:]))
    }

    /// Writes stamped + graded samples when STAMP_RENDER_DIR (and optionally STAMP_PHOTO, STAMP_LUT) is set.
    func testRenderStampSampleWhenRequested() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["STAMP_RENDER_DIR"], let photo = env["STAMP_PHOTO"],
              let source = CIImage(contentsOf: URL(fileURLWithPath: photo), options: [.applyOrientationProperty: true]) else {
            throw XCTSkip("set STAMP_RENDER_DIR and STAMP_PHOTO")
        }
        let scale = 1600 / max(source.extent.width, source.extent.height)
        let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let stamped = CameraFilmStampRenderer.apply(CameraFilmStamp(
            date: Date(), cameraLine: "iPhone 18 Pro Max  ·  24mm  f/1.78  ISO 64  1/120",
            placeLine: "Seongsu-dong, Seoul"), to: small)
        let context = CIContext()
        var outputs: [(String, CIImage)] = [("plain", stamped)]
        for path in (env["STAMP_LUTS"] ?? "").split(separator: ",") {
            let stem = URL(fileURLWithPath: String(path)).deletingPathExtension().lastPathComponent
            let lut = try CubeLUTParser().parse(String(contentsOfFile: String(path), encoding: .utf8),
                                                identifier: "shotguide-" + stem, name: stem, source: .builtIn)
            outputs.append((stem, try CameraLUTRenderer().filteredImage(stamped, lut: lut, intensity: 1)))
        }
        for (name, image) in outputs {
            try context.writePNGRepresentation(of: image, to: URL(fileURLWithPath: "\(out)/stamp_\(name).png"),
                                               format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        }
    }

    private func maximumRed(_ image: CIImage, in area: CGRect) throws -> Double {
        let maximum = image.cropped(to: area).applyingFilter("CIAreaMaximum", parameters: [
            kCIInputExtentKey: CIVector(cgRect: area)
        ])
        var rgba = [Float](repeating: 0, count: 4)
        CIContext().render(maximum, toBitmap: &rgba, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return Double(rgba[0])
    }
}
