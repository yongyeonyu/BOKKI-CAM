import CameraContracts
import CoreGraphics
import CoreImage
import ImageIO
import XCTest
@testable import CameraLUTRender

/// COLORREF1118: 10-bit HEIF and an attached HDR gain map.
final class CameraLUTHighBitOutputTests: XCTestCase {
    private let tenBit = CameraImageColorContract(
        input: .displayP3SDR8Full, working: .displayP3SDR8Full,
        output: CameraColorDescriptor(gamut: .displayP3, transferFunction: .sRGB, range: .full,
                                      bitDepth: .ten, dynamicRange: .sdr))
    private let canvas = CGRect(x: 0, y: 0, width: 256, height: 192)

    private func gradient() -> CIImage {
        CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 256, y: 0),
            "inputColor0": CIColor(red: 0.2, green: 0.3, blue: 0.4), "inputColor1": CIColor(red: 0.3, green: 0.4, blue: 0.5)
        ])!.outputImage!.cropped(to: canvas)
    }

    private func depth(_ data: Data) throws -> Int {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        return try XCTUnwrap(properties[kCGImagePropertyDepth] as? Int)
    }

    func testDefaultHEIFStaysEightBit() throws {
        let data = try CameraLUTRenderer().heifRepresentation(of: gradient())
        XCTAssertEqual(try depth(data), 8)
    }

    func testTenBitHEIFIsTenBitWithAndWithoutMetadata() throws {
        let renderer = CameraLUTRenderer()
        let plain = try renderer.heif10Representation(of: gradient(), colorContract: tenBit)
        XCTAssertEqual(try depth(plain), 10)
        let viaContract = try renderer.heifRepresentation(of: gradient(), colorContract: tenBit)
        XCTAssertEqual(try depth(viaContract), 10)
        let withMetadata = try renderer.heif10Representation(
            of: gradient(), colorContract: tenBit, properties: [kCGImagePropertyOrientation: 6])
        XCTAssertEqual(try depth(withMetadata), 10)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(withMetadata as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(properties[kCGImagePropertyOrientation] as? Int, 6)
    }

    private func hdrSource() throws -> Data {
        let gain = CIImage(color: CIColor(red: 0.8, green: 0.8, blue: 0.8)).cropped(to: canvas)
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let data = CIContext().heifRepresentation(of: gradient(), format: .RGBA8, colorSpace: space,
                                                        options: [.hdrGainMapImage: gain]),
              CameraLUTAuxiliaryImage.gainMap(inImageData: data) != nil else {
            throw XCTSkip("Core Image cannot write a gain map here")
        }
        return data
    }

    func testSourceGainMapIsAttachedToHEIFAndTenBitHEIFAndJPEG() throws {
        // STABOPT1214: Evaluate hdrSource() outside XCTUnwrap so XCTSkip propagates as a skip, not a failure.
        let sourceData = try hdrSource()
        let gainMap = try XCTUnwrap(CameraLUTAuxiliaryImage.gainMap(inImageData: sourceData))
        let renderer = CameraLUTRenderer()
        let outputs: [(String, Data)] = [
            ("heif", try renderer.heifRepresentation(of: gradient(), auxiliaryImages: [gainMap])),
            ("heif10", try renderer.heif10Representation(of: gradient(), colorContract: tenBit, auxiliaryImages: [gainMap])),
            ("jpeg", try renderer.jpegRepresentation(of: gradient(), auxiliaryImages: [gainMap]))
        ]
        for (name, data) in outputs {
            XCTAssertNotNil(CameraLUTAuxiliaryImage.gainMap(inImageData: data), "\(name) lost the gain map")
        }
        XCTAssertEqual(try depth(outputs[1].1), 10)
        XCTAssertNil(CameraLUTAuxiliaryImage.gainMap(inImageData: try renderer.heifRepresentation(of: gradient())))
    }
}
