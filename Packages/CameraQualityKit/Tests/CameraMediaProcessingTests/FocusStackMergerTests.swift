import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import CameraMediaProcessing

final class FocusStackMergerTests: XCTestCase {
    func testAlignsStableFramesAndEncodesRequestedFormats() async throws {
        let frames = try makeEncodedPatternFrames()
        let merger = FocusStackMerger()

        let jpegMerge = try await merger.merge(imageData: frames, outputFormat: .jpeg)
        let jpeg = try XCTUnwrap(jpegMerge)
        XCTAssertEqual(jpeg.referenceFrameIndex, 1)
        XCTAssertEqual(jpeg.alignedFrameCount, 2)
        XCTAssertTrue(jpeg.rejectedFrameIndices.isEmpty)
        XCTAssertGreaterThan(jpeg.data.count, 100)
        let jpegSource = try XCTUnwrap(CGImageSourceCreateWithData(jpeg.data as CFData, nil))
        let jpegType = try XCTUnwrap(CGImageSourceGetType(jpegSource))
        XCTAssertEqual(jpegType as String, UTType.jpeg.identifier)

        let heifMerge = try await merger.merge(imageData: frames, outputFormat: .heif)
        let heif = try XCTUnwrap(heifMerge)
        XCTAssertEqual(heif.alignedFrameCount, 2)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(heif.data as CFData, nil))
        let type = try XCTUnwrap(CGImageSourceGetType(source))
        XCTAssertEqual(type as String, UTType.heic.identifier)
    }

    func testFewerThanTwoFramesReturnsNilWithoutDecoding() async throws {
        let merged = try await FocusStackMerger().merge(
            imageData: [Data([0])],
            outputFormat: .jpeg
        )
        XCTAssertNil(merged)
    }

    func testInvalidFrameDataIsReported() async {
        do {
            _ = try await FocusStackMerger().merge(
                imageData: [Data([0]), Data([1])],
                outputFormat: .jpeg
            )
            XCTFail("Expected invalid image data to fail")
        } catch {
            XCTAssertEqual(error as? FocusStackMergeError, .invalidImageData)
        }
    }

    private func makeEncodedPatternFrames() throws -> [Data] {
        let context = CIContext(options: [.cacheIntermediates: false])
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        return try (0..<2).map { _ in
            let buffer = try makePatternedPixelBuffer(width: 128, height: 96)
            return try XCTUnwrap(context.jpegRepresentation(
                of: CIImage(cvPixelBuffer: buffer),
                colorSpace: colorSpace,
                options: [:]
            ))
        }
    }

    private func makePatternedPixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &pixelBuffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let baseAddress = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            let row = baseAddress.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width {
                let value = UInt8((x * 13 + y * 29 + ((x / 8 + y / 8) % 2) * 97) % 256)
                row[x * 4] = value
                row[x * 4 + 1] = UInt8(255 - Int(value))
                row[x * 4 + 2] = value
                row[x * 4 + 3] = 255
            }
        }
        return buffer
    }
}
