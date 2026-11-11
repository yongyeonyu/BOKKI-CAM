@preconcurrency import AVFoundation
import XCTest
@testable import CameraMediaProcessing

/// GRIDNIGHT1112: a partial colour dictionary made `AVAssetWriterInput` throw (uncatchable) and crash-looped the app.
final class CompositedVideoWriterColorPropertiesTests: XCTestCase {
    private let hlg: NSDictionary = [
        kCMFormatDescriptionExtension_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_2020,
        kCMFormatDescriptionExtension_TransferFunction: kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG,
        kCMFormatDescriptionExtension_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_2020
    ]

    func testCompleteTagsPassThroughAsExactlyThreeKeys() throws {
        let properties = try XCTUnwrap(CompositedVideoWriter.writerColorProperties(sourceExtensions: hlg))
        XCTAssertEqual(Set(properties.keys), [AVVideoColorPrimariesKey, AVVideoTransferFunctionKey, AVVideoYCbCrMatrixKey])
        XCTAssertEqual(properties[AVVideoTransferFunctionKey], AVVideoTransferFunction_ITU_R_2100_HLG)
        // The writer accepts it (a rejected dictionary would abort this process).
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: 1920, AVVideoHeightKey: 1080,
            AVVideoColorPropertiesKey: properties
        ])
        XCTAssertEqual(input.mediaType, .video)
    }

    func testAnyMissingTagMeansNoDictionary() {
        for missing in [kCMFormatDescriptionExtension_ColorPrimaries, kCMFormatDescriptionExtension_TransferFunction,
                        kCMFormatDescriptionExtension_YCbCrMatrix] {
            let partial = NSMutableDictionary(dictionary: hlg)
            partial.removeObject(forKey: missing)
            XCTAssertNil(CompositedVideoWriter.writerColorProperties(sourceExtensions: partial), "\(missing)")
        }
        XCTAssertNil(CompositedVideoWriter.writerColorProperties(sourceExtensions: [:]))
    }
}
