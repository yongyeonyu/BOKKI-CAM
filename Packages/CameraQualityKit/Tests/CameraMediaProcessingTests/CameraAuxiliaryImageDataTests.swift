import CoreImage
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import CameraMediaProcessing
import CameraLUTCore

/// HDRKEEP1101: a still graded with a look keeps the HDR gain map it was captured with.
final class CameraAuxiliaryImageDataTests: XCTestCase {
    private func hdrHEIC() throws -> Data {
        let canvas = CGRect(x: 0, y: 0, width: 256, height: 192)
        let sdr = CIImage(color: CIColor(red: 0.6, green: 0.5, blue: 0.4)).cropped(to: canvas)
        let gain = CIImage(color: CIColor(red: 0.8, green: 0.8, blue: 0.8)).cropped(to: canvas)
        let context = CIContext()
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let data = context.heifRepresentation(of: sdr, format: .RGBA8, colorSpace: space,
                                                    options: [.hdrGainMapImage: gain]) else {
            throw XCTSkip("Core Image cannot write a gain map here")
        }
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        guard CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeHDRGainMap) != nil
                || CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil else {
            throw XCTSkip("fixture carries no gain map on this OS")
        }
        return data
    }

    func testLookKeepsTheGainMap() throws {
        let original = try hdrHEIC()
        let text = (0..<(17 * 17 * 17)).map { i -> String in
            let r = Double(i % 17) / 16, g = Double((i / 17) % 17) / 16, b = Double(i / 289) / 16
            return "\(b) \(g) \(r)"
        }.joined(separator: "\n")
        let lut = try CubeLUTParser().parse("LUT_3D_SIZE 17\n" + text, identifier: "swap", name: "s", source: .builtIn)
        let graded = try CameraEncodedImageProcessor().process(originalData: original, lut: lut, intensity: 1,
                                                              outputFormat: .heif)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(graded.data as CFData, nil))
        let kept = [kCGImageAuxiliaryDataTypeHDRGainMap, kCGImageAuxiliaryDataTypeISOGainMap].contains {
            CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, $0) != nil
        }
        XCTAssertTrue(kept, "the graded still must keep its HDR gain map")
    }

    // RELREVIEW1122: a look photo is written upright, so its gain map must be turned with it.
    private let upContext = CIContext()

    func testUprightingTurnsTheGainMapWithThePicture() throws {
        let landscape = CIImage(color: CIColor(red: 0.5, green: 0.4, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 128, height: 64))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(try heicWithGainMap(landscape) as CFData, nil))
        let before = try gainMapSize(source)
        XCTAssertGreaterThan(before.width, before.height)

        for (orientation, swaps) in [(CGImagePropertyOrientation.right, true), (.left, true), (.down, false), (.up, false)] {
            let encoded = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(encoded, UTType.heic.identifier as CFString, 1, nil))
            let upright = try XCTUnwrap(upContext.createCGImage(landscape.oriented(orientation), from: landscape.oriented(orientation).extent))
            CGImageDestinationAddImage(destination, upright, [kCGImagePropertyOrientation: 1] as CFDictionary)
            let copied = CameraAuxiliaryImageData.copy(from: source, to: destination, uprighting: orientation)
            XCTAssertFalse(copied.isEmpty, "\(orientation)")
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            let after = try gainMapSize(try XCTUnwrap(CGImageSourceCreateWithData(encoded as CFData, nil)))
            XCTAssertEqual(after, swaps ? CGSize(width: before.height, height: before.width) : before, "\(orientation)")
        }
    }

    private func heicWithGainMap(_ image: CIImage) throws -> Data {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let gain = CIImage(color: CIColor(red: 0.8, green: 0.8, blue: 0.8)).cropped(to: image.extent)
        guard let data = upContext.heifRepresentation(of: image, format: .RGBA8, colorSpace: space, options: [.hdrGainMapImage: gain])
        else { throw XCTSkip("Core Image cannot write a gain map here") }
        return data
    }

    private func gainMapSize(_ source: CGImageSource) throws -> CGSize {
        for type in [kCGImageAuxiliaryDataTypeHDRGainMap, kCGImageAuxiliaryDataTypeISOGainMap] {
            if let info = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, type) as? [CFString: Any],
               let description = info[kCGImageAuxiliaryDataInfoDataDescription] as? [CFString: Any],
               let width = (description[kCGImagePropertyWidth] as? NSNumber)?.intValue,
               let height = (description[kCGImagePropertyHeight] as? NSNumber)?.intValue {
                return CGSize(width: width, height: height)
            }
        }
        throw XCTSkip("no gain map in the encoded file")
    }
}
