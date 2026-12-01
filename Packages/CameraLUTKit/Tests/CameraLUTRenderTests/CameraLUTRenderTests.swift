import CameraContracts
import CameraLUTCore
import CoreGraphics
import CoreImage
import ImageIO
import XCTest
@testable import CameraLUTRender

final class CameraLUTRenderTests: XCTestCase {
    private let sRGBContract = CameraImageColorContract(
        input: .sRGBSDR8Full,
        working: .sRGBSDR8Full,
        output: .sRGBSDR8Full
    )

    func testPreparedCubeIsStableAndCachedByContent() throws {
        let renderer = CameraLUTRenderer()
        let lut = try swapRedBlueLUT()
        let first = try renderer.prepare(lut)
        let second = try renderer.prepare(lut)

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.dimension, 2)
        XCTAssertEqual(first.rgbaFloatData.count, 8 * 4 * MemoryLayout<Float>.size)
    }

    /// ENGFILTER1202: the bytes `prepare` writes directly are the ones the old per-value list made, for a 17³ cube with
    /// values above 1 and below 0.
    func testPreparedBytesAreTheValuesInRGBAOrderWithAlphaOne() throws {
        var values: [LUTRGBFloat] = []
        for index in 0..<(17 * 17 * 17) {
            let x = Float(index)
            values.append(try LUTRGBFloat(red: sin(x) * 1.3, green: cos(x * 0.7), blue: x / 4913 - 0.2))
        }
        let expected: [Float] = values.flatMap { [$0.red, $0.green, $0.blue, 1] }
        XCTAssertEqual(CameraLUTRenderer.rgbaFloatData(values), expected.withUnsafeBytes { Data($0) })
        XCTAssertEqual(CameraLUTRenderer.rgbaFloatData([]), Data())
    }

    func testIntensityZeroHalfAndFullUseOneRendererContract() throws {
        let renderer = CameraLUTRenderer()
        let lut = try swapRedBlueLUT()
        let source = CIImage(color: CIColor(red: 1, green: 0, blue: 0))
            .cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))

        let zero = try pixel(
            from: renderer.filteredImage(
                source,
                lut: lut,
                intensity: 0,
                colorContract: sRGBContract
            )
        )
        let half = try pixel(
            from: renderer.filteredImage(
                source,
                lut: lut,
                intensity: 0.5,
                colorContract: sRGBContract
            )
        )
        let full = try pixel(
            from: renderer.filteredImage(
                source,
                lut: lut,
                intensity: 1,
                colorContract: sRGBContract
            )
        )

        XCTAssertEqual(zero[0], 255, accuracy: 1)
        XCTAssertEqual(zero[2], 0, accuracy: 1)
        XCTAssertEqual(half[0], 188, accuracy: 2)
        XCTAssertEqual(half[2], 188, accuracy: 2)
        XCTAssertEqual(full[0], 0, accuracy: 1)
        XCTAssertEqual(full[2], 255, accuracy: 1)
    }

    func testIdentityAndNonFiniteIntensityReturnSourceWithoutRendering() throws {
        let renderer = CameraLUTRenderer()
        let source = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.6))
            .cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        let identity = LUTCatalog.identity3D()

        let identityOutput = try renderer.filteredImage(
            source,
            lut: identity,
            intensity: 1,
            colorContract: sRGBContract
        )
        let nonFiniteOutput = try renderer.filteredImage(
            source,
            lut: try swapRedBlueLUT(),
            intensity: .nan,
            colorContract: sRGBContract
        )

        XCTAssertEqual(identityOutput, source)
        XCTAssertEqual(nonFiniteOutput, source)
    }

    func testJPEGRepresentationPreservesSuppliedImageProperties() throws {
        let renderer = CameraLUTRenderer()
        let source = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.6))
            .cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        let data = try renderer.jpegRepresentation(
            of: source,
            colorContract: sRGBContract,
            properties: [kCGImagePropertyOrientation: 6]
        )
        let imageSource = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]
        )

        XCTAssertEqual((properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue, 6)
    }

    func testColorContractsResolveSRGBP3Rec709AndHDRWorkingFormats() throws {
        let renderer = CameraLUTRenderer()
        XCTAssertNotNil(try renderer.colorSpace(for: .sRGBSDR8Full))
        XCTAssertNotNil(try renderer.colorSpace(for: .displayP3SDR8Full))
        XCTAssertNotNil(try renderer.colorSpace(for: .rec709SDR8Video))
        XCTAssertNotNil(try renderer.colorSpace(for: .rec2020HDR10Video))
        XCTAssertNotNil(try renderer.colorSpace(for: .rec2020HLG10Video))
        XCTAssertNotNil(try renderer.colorSpace(for: .displayP3HDR10Video))
        XCTAssertNotNil(try renderer.colorSpace(for: .displayP3HLG10Video))
        XCTAssertEqual(try renderer.workingFormat(for: .sRGBSDR8Full), .RGBA8)
        XCTAssertEqual(try renderer.workingFormat(for: .rec2020HDR10Video), .RGBAh)
    }

    func testInvalidEightBitHDRContractIsRejected() {
        let invalid = CameraColorDescriptor(
            gamut: .rec2020,
            transferFunction: .hlg,
            range: .video,
            bitDepth: .eight,
            dynamicRange: .hdr
        )
        XCTAssertThrowsError(try CameraLUTRenderer().workingFormat(for: invalid)) { error in
            XCTAssertEqual(error as? CameraLUTRenderError, .invalidColorContract)
        }
    }

    private func pixel(from image: CIImage) throws -> [UInt8] {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.cacheIntermediates: false]).render(
            image,
            toBitmap: &bytes,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: colorSpace
        )
        return bytes
    }

    private func swapRedBlueLUT() throws -> CubeLUT {
        try CubeLUTParser().parse(
            """
            LUT_3D_SIZE 2
            0 0 0
            0 0 1
            0 1 0
            0 1 1
            1 0 0
            1 0 1
            1 1 0
            1 1 1
            """,
            identifier: "swap-red-blue"
        )
    }
}
