import AVFoundation
import CameraContracts
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import CameraLUTRender

/// COLORREF1118: the reference BOKKI CAM writes and BOKKI Filter reads.
final class CameraColorReferenceTests: XCTestCase {
    private let reference = CameraColorReference(
        matrix: [1.02, -0.01, -0.01, 0.0, 0.98, 0.02, 0.01, -0.02, 1.01],
        chartID: "bokki-chart-v2", focus: "skin", deviceModel: "iPhone19,7", cameraID: "back-wide",
        createdAt: Date(timeIntervalSince1970: 1_790_000_000.123), appliedToPixels: true)

    func testJSONRoundTripKeepsEveryFieldWithStableKeyOrder() throws {
        let text = try reference.jsonString()
        XCTAssertEqual(try CameraColorReference.decode(json: text), reference)
        XCTAssertEqual(text, try reference.jsonString())
        let order = ["appliedToPixels", "cameraID", "chartID", "createdAt", "deviceModel", "focus", "matrix", "version"]
        let positions = order.map { text.range(of: "\"\($0)\"")!.lowerBound }
        XCTAssertEqual(positions, positions.sorted())
        var noFocus = reference
        noFocus.focus = nil
        XCTAssertEqual(try CameraColorReference.decode(json: try noFocus.jsonData()), noFocus)
    }

    func testUnknownFutureFieldsAreIgnored() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: reference.jsonData()) as? [String: Any])
        object["version"] = 7
        object["somethingNew"] = ["a": 1]
        let data = try JSONSerialization.data(withJSONObject: object)
        let decoded = try CameraColorReference.decode(json: data)
        XCTAssertEqual(decoded.version, 7)
        XCTAssertEqual(decoded.matrix, reference.matrix)
    }

    func testBadMatricesAreRejected() throws {
        for matrix in [[Double](), Array(repeating: 1, count: 8), Array(repeating: 1, count: 10),
                       [1, 0, 0, 0, 1, 0, 0, 0, .nan], [1, 0, 0, 0, 1, 0, 0, 0, .infinity]] {
            var bad = reference
            bad.matrix = matrix
            XCTAssertThrowsError(try bad.jsonData())
            XCTAssertThrowsError(try bad.writing(into: nil))
            XCTAssertNil(bad.embedding(inImageData: try heic()))
        }
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: reference.jsonData()) as? [String: Any])
        object["matrix"] = [1, 2, 3]
        XCTAssertThrowsError(try CameraColorReference.decode(json: JSONSerialization.data(withJSONObject: object)))
        object["matrix"] = "nope"
        XCTAssertThrowsError(try CameraColorReference.decode(json: JSONSerialization.data(withJSONObject: object)))
        XCTAssertThrowsError(try CameraColorReference.decode(json: "{}"))
    }

    func testApplyUsesTheProfileMatrixConversion() throws {
        let image = CIImage(color: CIColor(red: 0.5, green: 0.3, blue: 0.2)).cropped(to: CGRect(x: 0, y: 0, width: 2, height: 2))
        let identity = CameraColorReference.apply(matrix: [1, 0, 0, 0, 1, 0, 0, 0, 1], to: image)
        let context = CIContext()
        let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        func pixel(_ image: CIImage) -> [Float] {
            var out = [Float](repeating: 0, count: 4)
            context.render(image, toBitmap: &out, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBAf, colorSpace: space)
            return out
        }
        XCTAssertEqual(pixel(identity)[0], pixel(image)[0], accuracy: 1e-4)
        let shifted = pixel(reference.apply(to: image))
        XCTAssertNotEqual(shifted[0], pixel(image)[0], accuracy: 1e-4)
        // 9 values only: anything else leaves the picture alone.
        XCTAssertEqual(pixel(CameraColorReference.apply(matrix: [1], to: image)), pixel(image))
    }

    // MARK: video

    func testQuickTimeItemRoundTripsThroughAnInMemoryList() throws {
        let other = AVMutableMetadataItem()
        other.identifier = .commonIdentifierMake
        other.value = "Apple" as NSString
        let item = try reference.quickTimeMetadataItem()
        XCTAssertEqual(item.identifier, CameraColorReference.quickTimeIdentifier)
        XCTAssertEqual(CameraColorReference.quickTimeIdentifier.rawValue, "mdta/com.bokki.colorreference")
        XCTAssertEqual(CameraColorReference.reference(in: [other, item]), reference)
        XCTAssertNil(CameraColorReference.reference(in: [other]))
    }

    func testQuickTimeItemSurvivesAWrittenMovie() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("colorref-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let make = AVMutableMetadataItem()
        make.identifier = .commonIdentifierMake
        make.value = "Apple" as NSString
        writer.metadata = [make, try reference.quickTimeMetadataItem()]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<3 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            XCTAssertTrue(adaptor.append(try XCTUnwrap(buffer), withPresentationTime: CMTime(value: Int64(frame), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")

        let items = try await AVURLAsset(url: url).load(.metadata)
        let read = await CameraColorReference.loadReference(from: items)
        XCTAssertEqual(read, reference)
    }

    // MARK: photo

    func testXMPRoundTripOnHEICAndJPEGKeepsOtherMetadata() throws {
        for type in [UTType.heic, UTType.jpeg] {
            let original = try encoded(type: type)
            XCTAssertNil(CameraColorReference.reference(inImageData: original))
            let embedded = try XCTUnwrap(reference.embedding(inImageData: original), type.identifier)
            XCTAssertEqual(CameraColorReference.reference(inImageData: embedded), reference, type.identifier)

            let before = try XCTUnwrap(CGImageSourceCreateWithData(original as CFData, nil))
            let after = try XCTUnwrap(CGImageSourceCreateWithData(embedded as CFData, nil))
            let a = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(before, 0, nil) as? [CFString: Any])
            let b = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(after, 0, nil) as? [CFString: Any])
            XCTAssertEqual((b[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] as? String, "TestPhone")
            XCTAssertEqual((b[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifUserComment] as? String, "keep me")
            XCTAssertEqual(a[kCGImagePropertyPixelWidth] as? Int, b[kCGImagePropertyPixelWidth] as? Int)
            XCTAssertEqual(a[kCGImagePropertyOrientation] as? Int, b[kCGImagePropertyOrientation] as? Int)
            let pixelsBefore = try XCTUnwrap(CGImageSourceCreateImageAtIndex(before, 0, nil)?.dataProvider?.data as Data?)
            let pixelsAfter = try XCTUnwrap(CGImageSourceCreateImageAtIndex(after, 0, nil)?.dataProvider?.data as Data?)
            if type == .heic { XCTAssertEqual(pixelsBefore, pixelsAfter, "HEIC copy keeps the encoded pixels") }

            // Writing again replaces the value; other XMP stays.
            var second = reference
            second.appliedToPixels = false
            let twice = try XCTUnwrap(second.embedding(inImageData: embedded))
            XCTAssertEqual(CameraColorReference.reference(inImageData: twice), second)
        }
    }

    func testMetadataFunctionsRoundTripWithoutAFile() throws {
        let metadata = try reference.writing(into: nil)
        XCTAssertEqual(CameraColorReference.reference(in: metadata), reference)
        XCTAssertEqual(CameraColorReference.xmpNamespaceURI, "https://bokki.app/ns/colorreference/1.0/")
        XCTAssertEqual("\(CameraColorReference.xmpPrefix):\(CameraColorReference.xmpPropertyName)", "bokkicr:ColorReference")
    }

    func testRendererWritesTheReferenceWithAnOutput() throws {
        let renderer = CameraLUTRenderer()
        let image = CIImage(color: CIColor(red: 0.4, green: 0.5, blue: 0.6)).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
        let metadata = try reference.writing(into: nil)
        let heif = try renderer.heifRepresentation(of: image, metadata: metadata)
        XCTAssertEqual(CameraColorReference.reference(inImageData: heif), reference)
        let jpeg = try renderer.jpegRepresentation(of: image, metadata: metadata)
        XCTAssertEqual(CameraColorReference.reference(inImageData: jpeg), reference)
    }

    // MARK: fixtures

    private func heic() throws -> Data { try encoded(type: .heic) }

    private func encoded(type: UTType) throws -> Data {
        let size = 64
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for y in 0..<size {
            context.setFillColor(CGColor(red: CGFloat(y) / 64, green: 0.4, blue: 0.7, alpha: 1))
            context.fill(CGRect(x: 0, y: y, width: size, height: 1))
        }
        let image = try XCTUnwrap(context.makeImage())
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "TestPhone"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "keep me"],
            kCGImageDestinationLossyCompressionQuality: 0.9
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }
}
