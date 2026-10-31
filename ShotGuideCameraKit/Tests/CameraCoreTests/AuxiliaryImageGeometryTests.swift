import CoreImage
import ImageIO
import XCTest
@testable import CameraCore

/// HDRKEEP1101: a levelled still keeps its HDR gain map, cropped to the same field.
final class AuxiliaryImageGeometryTests: XCTestCase {
    func testLevellingKeepsAndTransformsTheGainMap() throws {
        let canvas = CGRect(x: 0, y: 0, width: 400, height: 300)
        let picture = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: canvas)
        // Gain map: bright on the left half, dark on the right, so geometry is visible.
        let gain = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 300))
            .composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas))
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let heic = CIContext().heifRepresentation(of: picture, format: .RGBA8, colorSpace: space,
                                                        options: [.hdrGainMapImage: gain]),
              let src = CGImageSourceCreateWithData(heic as CFData, nil),
              CGImageSourceCopyAuxiliaryDataInfoAtIndex(src, 0, kCGImageAuxiliaryDataTypeHDRGainMap) != nil
                || CGImageSourceCopyAuxiliaryDataInfoAtIndex(src, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil else {
            throw XCTSkip("Core Image cannot write a gain map here")
        }
        let levelled = try XCTUnwrap(HorizonLeveling.level(heic, rollRadians: 0.05, outputFormat: .heic))
        let out = try XCTUnwrap(CGImageSourceCreateWithData(levelled as CFData, nil))
        let info: [CFString: Any]? = [kCGImageAuxiliaryDataTypeHDRGainMap, kCGImageAuxiliaryDataTypeISOGainMap]
            .compactMap { CGImageSourceCopyAuxiliaryDataInfoAtIndex(out, 0, $0) as? [CFString: Any] }.first
        let gainInfo = try XCTUnwrap(info, "the levelled still must keep its gain map")
        let description = try XCTUnwrap(gainInfo[kCGImageAuxiliaryDataInfoDataDescription] as? [CFString: Any])
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(out, 0, nil) as? [CFString: Any])
        let mainW = try XCTUnwrap(props[kCGImagePropertyPixelWidth] as? Int)
        let mainH = try XCTUnwrap(props[kCGImagePropertyPixelHeight] as? Int)
        let gainW = try XCTUnwrap((description[kCGImagePropertyWidth] as? NSNumber)?.doubleValue)
        let gainH = try XCTUnwrap((description[kCGImagePropertyHeight] as? NSNumber)?.doubleValue)
        // Same aspect as the levelled picture (within a pixel of rounding).
        XCTAssertEqual(gainW / gainH, Double(mainW) / Double(mainH), accuracy: 0.03)
        XCTAssertLessThan(mainW, 400, "levelling crops the picture")
    }
}
