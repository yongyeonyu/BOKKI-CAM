import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import XCTest
import CameraLUTRender
@testable import CameraMediaProcessing

final class EncodedPhotoMetadataWriterTests: XCTestCase {
    func testJPEGAndHEIFPreserveDecodedPixelsColorOrientationAndCameraMetadata() throws {
        for type in ["public.jpeg", "public.heic"] {
            let original = try fixture(type: type)
            let result = try XCTUnwrap(EncodedPhotoMetadataWriter.copying(original, updating: updates))
            let source = try XCTUnwrap(CGImageSourceCreateWithData(original as CFData, nil))
            let copied = try XCTUnwrap(CGImageSourceCreateWithData(result as CFData, nil))
            let before = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let after = try XCTUnwrap(CGImageSourceCreateImageAtIndex(copied, 0, nil))
            XCTAssertEqual(before.width, after.width)
            XCTAssertEqual(before.height, after.height)
            XCTAssertEqual(before.bitsPerComponent, after.bitsPerComponent)
            XCTAssertEqual(before.colorSpace?.name, after.colorSpace?.name)
            XCTAssertEqual(before.dataProvider?.data as Data?, after.dataProvider?.data as Data?)
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(copied, 0, nil) as? [CFString: Any])
            XCTAssertEqual(properties[kCGImagePropertyOrientation] as? Int, 6)
            let exif = try XCTUnwrap(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])
            XCTAssertEqual(exif[kCGImagePropertyExifUserComment] as? String, "ShotGuide;request_id=PHFAST1006")
            XCTAssertEqual(try XCTUnwrap(exif[kCGImagePropertyExifExposureTime] as? Double), 1 / 60, accuracy: 1e-12)
            XCTAssertEqual(exif[kCGImagePropertyExifISOSpeedRatings] as? [Int], [100])
            let originalProperties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            let originalExif = try XCTUnwrap(originalProperties[kCGImagePropertyExifDictionary] as? [CFString: Any])
            XCTAssertEqual(try XCTUnwrap(exif[kCGImagePropertyExifBrightnessValue] as? Double),
                try XCTUnwrap(originalExif[kCGImagePropertyExifBrightnessValue] as? Double), accuracy: 1e-7)
            for property in [kCGImagePropertyExifFNumber, kCGImagePropertyExifApertureValue,
                             kCGImagePropertyExifShutterSpeedValue] {
                XCTAssertEqual(try XCTUnwrap(exif[property] as? Double),
                    try XCTUnwrap(originalExif[property] as? Double), accuracy: 1e-7)
            }
        }
    }

    func testGPSUsesExactUTCDayClockHemisphereAndBelowSeaLevelAltitude() throws {
        let original = try fixture(type: "public.heic")
        var edited = updates
        edited[kCGImagePropertyGPSDictionary] = [
            kCGImagePropertyGPSLatitude: 33.5, kCGImagePropertyGPSLatitudeRef: "S",
            kCGImagePropertyGPSLongitude: 70.25, kCGImagePropertyGPSLongitudeRef: "W",
            kCGImagePropertyGPSAltitude: 12, kCGImagePropertyGPSAltitudeRef: 1,
            kCGImagePropertyGPSDateStamp: "2026:10:05", kCGImagePropertyGPSTimeStamp: "23:59:59.125000",
            kCGImagePropertyGPSHPositioningError: 5
        ]
        let result = try XCTUnwrap(EncodedPhotoMetadataWriter.copying(original, updating: edited))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(result as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let gps = try XCTUnwrap(properties[kCGImagePropertyGPSDictionary] as? [CFString: Any])
        XCTAssertEqual(gps[kCGImagePropertyGPSLatitude] as? Double, 33.5)
        XCTAssertEqual(gps[kCGImagePropertyGPSLatitudeRef] as? String, "S")
        XCTAssertEqual(gps[kCGImagePropertyGPSLongitude] as? Double, 70.25)
        XCTAssertEqual(gps[kCGImagePropertyGPSLongitudeRef] as? String, "W")
        XCTAssertEqual(gps[kCGImagePropertyGPSAltitudeRef] as? Int, 1)
        XCTAssertEqual(gps[kCGImagePropertyGPSDateStamp] as? String, "2026:10:05")
        XCTAssertTrue((gps[kCGImagePropertyGPSTimeStamp] as? String ?? "").hasPrefix("23:59:59"))
    }

    func testCopyRetainsEmbeddedDisparityPixelsAndRejectsInvalidData() throws {
        let original = try fixture(type: "public.heic", depth: true)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(original as CFData, nil))
        let auxiliary = try XCTUnwrap(CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0,
            kCGImageAuxiliaryDataTypeDisparity) as? [CFString: Any])
        let result = try XCTUnwrap(EncodedPhotoMetadataWriter.copying(original, updating: updates))
        let copied = try XCTUnwrap(CGImageSourceCreateWithData(result as CFData, nil))
        let after = try XCTUnwrap(CGImageSourceCopyAuxiliaryDataInfoAtIndex(copied, 0,
            kCGImageAuxiliaryDataTypeDisparity) as? [CFString: Any])
        XCTAssertEqual(auxiliary[kCGImageAuxiliaryDataInfoData] as? Data,
                       after[kCGImageAuxiliaryDataInfoData] as? Data)
        let beforeMetadata = try XCTUnwrap(auxiliary[kCGImageAuxiliaryDataInfoMetadata]) as! CGImageMetadata
        let afterMetadata = try XCTUnwrap(after[kCGImageAuxiliaryDataInfoMetadata]) as! CGImageMetadata
        XCTAssertEqual(CGImageMetadataCreateXMPData(beforeMetadata, nil) as Data?,
                       CGImageMetadataCreateXMPData(afterMetadata, nil) as Data?)
        XCTAssertNil(EncodedPhotoMetadataWriter.copying(Data([0, 1, 2]), updating: updates))
    }

    func testUnrepresentableUnicodeCommentRequestsTheExistingFallback() throws {
        var edited = updates
        edited[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifUserComment: "ShotGuide;한글 촬영 정보"]
        for type in ["public.jpeg", "public.heic"] {
            XCTAssertNil(EncodedPhotoMetadataWriter.copying(try fixture(type: type), updating: edited),
                         "ImageIO must not silently replace the requested comment with question marks")
        }
    }

    /// COLORREF1118: the XMP group travels on the lossless copy path (no failure callback, pixels kept).
    func testColorReferenceIsWrittenOnTheLosslessCopyPath() throws {
        let reference = CameraColorReference(
            matrix: [1, 0, 0, 0, 1, 0, 0, 0, 1], chartID: "cc24", deviceModel: "iPhone19,7", cameraID: "back",
            createdAt: Date(timeIntervalSince1970: 1_790_000_000), appliedToPixels: false)
        for (type, depth) in [("public.jpeg", false), ("public.heic", false), ("public.heic", true)] {
            let original = try fixture(type: type, depth: depth)
            var failure: String?
            let result = try XCTUnwrap(EncodedPhotoMetadataWriter.copying(
                original, updating: updates, colorReference: .set(reference), onFailure: { failure = $0 }), "\(type) \(depth)")
            XCTAssertNil(failure)
            XCTAssertEqual(CameraColorReference.reference(inImageData: result), reference)
            let before = try XCTUnwrap(CGImageSourceCreateImageAtIndex(try XCTUnwrap(CGImageSourceCreateWithData(original as CFData, nil)), 0, nil))
            let after = try XCTUnwrap(CGImageSourceCreateImageAtIndex(try XCTUnwrap(CGImageSourceCreateWithData(result as CFData, nil)), 0, nil))
            XCTAssertEqual(before.dataProvider?.data as Data?, after.dataProvider?.data as Data?)
            // A later copy without a reference keeps the one already there.
            let again = try XCTUnwrap(EncodedPhotoMetadataWriter.copying(result, updating: updates))
            XCTAssertEqual(CameraColorReference.reference(inImageData: again), reference)
            // `.remove` takes it out; `.set` replaces it.
            let removed = try XCTUnwrap(EncodedPhotoMetadataWriter.copying(
                result, updating: updates, colorReference: .remove, onFailure: { failure = $0 }), "\(type) remove")
            XCTAssertNil(failure)
            XCTAssertNil(CameraColorReference.reference(inImageData: removed))
            var applied = reference
            applied.appliedToPixels = true
            let replaced = try XCTUnwrap(EncodedPhotoMetadataWriter.copying(
                result, updating: updates, colorReference: .exactly(applied)))
            XCTAssertEqual(CameraColorReference.reference(inImageData: replaced), applied)
            XCTAssertNil(CameraColorReference.reference(inImageData: try XCTUnwrap(EncodedPhotoMetadataWriter.copying(
                result, updating: updates, colorReference: .exactly(nil)))))
        }
    }

    private var updates: [CFString: [CFString: Any]] {
        [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple", kCGImagePropertyTIFFModel: "Test Device"],
         kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "ShotGuide;request_id=PHFAST1006"]]
    }

    private func fixture(type: String, depth: Bool = false) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 128, height: 96, bitsPerComponent: 8,
            bytesPerRow: 128 * 4, space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3)),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for y in 0..<96 {
            context.setFillColor(CGColor(red: CGFloat(y) / 96, green: 0.3, blue: 0.7, alpha: 1))
            context.fill(CGRect(x: 0, y: y, width: 128, height: 1))
        }
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [
            kCGImageDestinationLossyCompressionQuality: 0.95, kCGImagePropertyOrientation: 6,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Original", kCGImagePropertyTIFFModel: "Original"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifExposureTime: 1.0 / 60,
                kCGImagePropertyExifBrightnessValue: -8.228741227792881,
                kCGImagePropertyExifFNumber: 3.999165296572657,
                kCGImagePropertyExifApertureValue: 3.999397825085898,
                kCGImagePropertyExifShutterSpeedValue: 5.154929922571792,
                kCGImagePropertyExifISOSpeedRatings: [100]]
        ] as CFDictionary)
        if depth {
            let values = [Float](repeating: 0.25, count: 16 * 12)
            let pixels = values.withUnsafeBytes { Data($0) }
            let metadata = CGImageMetadataCreateMutable()
            XCTAssertTrue(CGImageMetadataSetValueMatchingImageProperty(metadata,
                kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFImageDescription,
                "PHFAST1006-disparity-calibration-fixture" as CFString))
            CGImageDestinationAddAuxiliaryDataInfo(destination, kCGImageAuxiliaryDataTypeDisparity, [
                kCGImageAuxiliaryDataInfoData: pixels,
                kCGImageAuxiliaryDataInfoMetadata: metadata,
                kCGImageAuxiliaryDataInfoDataDescription: ["Width": 16, "Height": 12, "BytesPerRow": 16 * 4,
                    "PixelFormat": kCVPixelFormatType_DisparityFloat32]
            ] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
