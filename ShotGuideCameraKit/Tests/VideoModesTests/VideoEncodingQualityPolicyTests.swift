import CameraContracts
import XCTest
@testable import VideoModes

final class VideoEncodingQualityPolicyTests: XCTestCase {
    func testHEVCTargetsRasterAndRateWithoutLoweringRecommendedBitrate() {
        let plan = VideoEncodingQualityPolicy.plan(
            for: .hevc,
            width: 3_840,
            height: 2_160,
            requestedFrameRate: 30,
            recommendedAverageBitRate: 0,
            hdrEnabled: true,
            mode: .video
        )

        XCTAssertEqual(plan?.frameRate, 30)
        XCTAssertEqual(plan?.appliedAverageBitRate, 22_394_880)
        XCTAssertTrue(plan?.wantsHDR == true)
        XCTAssertTrue(plan?.appliesHEVCMain10Profile == true)

        let recommendationFloor = VideoEncodingQualityPolicy.plan(
            for: .hevc,
            width: 3_840,
            height: 2_160,
            requestedFrameRate: 30,
            recommendedAverageBitRate: 30_000_000,
            hdrEnabled: true,
            mode: .video
        )
        XCTAssertEqual(recommendationFloor?.appliedAverageBitRate, 30_000_000)
    }

    func testH264UsesItsExistingBitsPerPixelRateAndHDRDoesNotSelectMain10() {
        let plan = VideoEncodingQualityPolicy.plan(
            for: .h264,
            width: 1_920,
            height: 1_080,
            requestedFrameRate: 30,
            recommendedAverageBitRate: 1,
            hdrEnabled: true,
            mode: .video
        )

        XCTAssertEqual(plan?.appliedAverageBitRate, 8_709_120)
        XCTAssertTrue(plan?.wantsHDR == true)
        XCTAssertFalse(plan?.appliesHEVCMain10Profile == true)
    }

    func testExperimentalCodecKeepsHEVCBitrateFactorWithoutMain10Override() {
        let plan = VideoEncodingQualityPolicy.plan(
            for: .av1Experimental,
            width: 1_920,
            height: 1_080,
            requestedFrameRate: 30,
            recommendedAverageBitRate: 0,
            hdrEnabled: true,
            mode: .video
        )

        XCTAssertEqual(plan?.appliedAverageBitRate, 5_598_720)
        XCTAssertTrue(plan?.wantsHDR == true)
        XCTAssertFalse(plan?.appliesHEVCMain10Profile == true)
    }

    func testPortraitSuppressesHDRProfileAndProResIsUntouched() {
        let portrait = VideoEncodingQualityPolicy.plan(
            for: .hevc,
            width: 1_920,
            height: 1_080,
            requestedFrameRate: 30,
            recommendedAverageBitRate: 0,
            hdrEnabled: true,
            mode: .portrait
        )

        XCTAssertFalse(portrait?.wantsHDR == true)
        XCTAssertFalse(portrait?.appliesHEVCMain10Profile == true)
        XCTAssertNil(
            VideoEncodingQualityPolicy.plan(
                for: .proRes422,
                width: 3_840,
                height: 2_160,
                requestedFrameRate: 30,
                recommendedAverageBitRate: 0,
                hdrEnabled: true,
                mode: .video
            )
        )
    }

    func testRequestedFrameRateIsClampedAndInvalidRasterReturnsNoPlan() {
        let lowRate = VideoEncodingQualityPolicy.plan(
            for: .hevc,
            width: 1_920,
            height: 1_080,
            requestedFrameRate: 1,
            recommendedAverageBitRate: 0,
            hdrEnabled: false,
            mode: .video
        )
        let highRate = VideoEncodingQualityPolicy.plan(
            for: .hevc,
            width: 1_920,
            height: 1_080,
            requestedFrameRate: 300,
            recommendedAverageBitRate: 0,
            hdrEnabled: false,
            mode: .video
        )

        XCTAssertEqual(lowRate?.frameRate, 24)
        XCTAssertEqual(highRate?.frameRate, 240)
        XCTAssertEqual(highRate?.appliedAverageBitRate, 44_789_760)
        XCTAssertNil(
            VideoEncodingQualityPolicy.plan(
                for: .hevc,
                width: 1_920,
                height: 0,
                requestedFrameRate: 30,
                recommendedAverageBitRate: 0,
                hdrEnabled: false,
                mode: .video
            )
        )
        XCTAssertNil(
            VideoEncodingQualityPolicy.plan(
                for: .hevc,
                width: Int.max,
                height: Int.max,
                requestedFrameRate: 30,
                recommendedAverageBitRate: 0,
                hdrEnabled: false,
                mode: .video
            )
        )
    }
}
