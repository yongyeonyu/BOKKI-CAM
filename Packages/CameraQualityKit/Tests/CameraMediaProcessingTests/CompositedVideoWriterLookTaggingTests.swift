@preconcurrency import AVFoundation
import CameraContracts
import CameraQualityCore
import VideoToolbox
import XCTest
@testable import CameraMediaProcessing

/// LOGFILM1122: the writer's colour dictionary follows the take's plan.
final class CompositedVideoWriterLookTaggingTests: XCTestCase {
    /// An Apple Log source as the camera tags it: no transfer function the writer could repeat.
    private let log: NSDictionary = [
        kCMFormatDescriptionExtension_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_2020,
        kCMFormatDescriptionExtension_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_2020
    ]
    private let hlg: NSDictionary = [
        kCMFormatDescriptionExtension_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_2020,
        kCMFormatDescriptionExtension_TransferFunction: kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG,
        kCMFormatDescriptionExtension_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_2020
    ]

    func testPolicyNamesAreAVFoundationsConstants() {
        XCTAssertEqual(CameraVideoFileColorTags.rec709.colorPrimaries, AVVideoColorPrimaries_ITU_R_709_2)
        XCTAssertEqual(CameraVideoFileColorTags.rec709.transferFunction, AVVideoTransferFunction_ITU_R_709_2)
        XCTAssertEqual(CameraVideoFileColorTags.rec709.yCbCrMatrix, AVVideoYCbCrMatrix_ITU_R_709_2)
        XCTAssertEqual(CameraVideoFileColorTags.displayP3.colorPrimaries, AVVideoColorPrimaries_P3_D65)
        XCTAssertEqual(CameraVideoFileColorTags.hlg2020.colorPrimaries, AVVideoColorPrimaries_ITU_R_2020)
        XCTAssertEqual(CameraVideoFileColorTags.hlg2020.transferFunction, AVVideoTransferFunction_ITU_R_2100_HLG)
        XCTAssertEqual(CameraVideoFileColorTags.hlg2020.yCbCrMatrix, AVVideoYCbCrMatrix_ITU_R_2020)
        XCTAssertEqual(CameraVideoFileColorTags.pq2020.transferFunction, AVVideoTransferFunction_SMPTE_ST_2084_PQ)
    }

    func testLogOriginalGivesTheWriterNoDictionary() {
        let plan = CameraVideoColorProfilePolicy.recordingPlan(
            source: .appleLog, sourceGamut: .rec2020, hasLook: true, mode: .originalWithMonitoring)
        XCTAssertNil(CompositedVideoWriter.writerColorProperties(sourceExtensions: log, tagging: plan.fileTagging))
    }

    func testBakedLogLookWritesAllThreeTagsAndTheWriterTakesThem() throws {
        for (gamut, primaries) in [(CameraColorGamutChoice.rec709, AVVideoColorPrimaries_ITU_R_709_2),
                                   (.displayP3, AVVideoColorPrimaries_P3_D65)] {
            let plan = CameraVideoColorProfilePolicy.recordingPlan(
                source: .appleLog, sourceGamut: .rec2020, hasLook: true, mode: .bakedLook, bakedGamut: gamut.value)
            let properties = try XCTUnwrap(
                CompositedVideoWriter.writerColorProperties(sourceExtensions: log, tagging: plan.fileTagging))
            XCTAssertEqual(properties, [
                AVVideoColorPrimariesKey: primaries,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ])
            // A rejected dictionary would abort this process (GRIDNIGHT1112).
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: 3840, AVVideoHeightKey: 2160,
                AVVideoColorPropertiesKey: properties,
                AVVideoCompressionPropertiesKey: [AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel]
            ]
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("logfilm-\(UUID().uuidString).mov")
            let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
            XCTAssertTrue(writer.canApply(outputSettings: settings, forMediaType: .video))
        }
    }

    func testALookGradedInTheSourceEncodingKeepsTheSourceTags() throws {
        let plan = CameraVideoColorProfilePolicy.recordingPlan(
            source: .hlg, sourceGamut: .rec2020, hasLook: true, mode: .bakedLook)
        let properties = try XCTUnwrap(
            CompositedVideoWriter.writerColorProperties(sourceExtensions: hlg, tagging: plan.fileTagging))
        XCTAssertEqual(properties[AVVideoTransferFunctionKey], AVVideoTransferFunction_ITU_R_2100_HLG)
        XCTAssertEqual(properties[AVVideoColorPrimariesKey], CameraVideoFileColorTags.tags(for: plan.fileColor!)?.colorPrimaries)
        XCTAssertEqual(properties[AVVideoYCbCrMatrixKey], CameraVideoFileColorTags.tags(for: plan.fileColor!)?.yCbCrMatrix)
    }
}

private enum CameraColorGamutChoice {
    case rec709, displayP3
    var value: CameraContracts.CameraColorGamut { self == .rec709 ? .rec709 : .displayP3 }
}
