import CoreVideo
import XCTest
@testable import VideoModes

final class VideoDataPixelFormatPolicyTests: XCTestCase {
    func testHDRPrefersTenBitVideoRangeWhenAvailable() {
        let fullRange = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        let tenBit = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange

        XCTAssertEqual(
            VideoDataPixelFormatPolicy.preferredPixelFormat(
                available: [fullRange, tenBit],
                hdrEnabled: true
            ),
            tenBit
        )
    }

    func testSDRPrefersEightBitFullRangeOverTenBit() {
        let fullRange = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        let tenBit = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange

        XCTAssertEqual(
            VideoDataPixelFormatPolicy.preferredPixelFormat(
                available: [tenBit, fullRange],
                hdrEnabled: false
            ),
            fullRange
        )
    }

    func testHDRFallsBackToEightBitFullRangeWithoutTenBit() {
        let fullRange = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange

        XCTAssertEqual(
            VideoDataPixelFormatPolicy.preferredPixelFormat(
                available: [fullRange],
                hdrEnabled: true
            ),
            fullRange
        )
    }

    func testUsesEightBitVideoRangeWhenFullRangeIsUnavailable() {
        let videoRange = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

        XCTAssertEqual(
            VideoDataPixelFormatPolicy.preferredPixelFormat(
                available: [videoRange],
                hdrEnabled: false
            ),
            videoRange
        )
    }

    func testUnknownFormatFallbackPreservesAvailableOrder() {
        let available: [OSType] = [0xDEAD_BEEF, 0xFEED_FACE]

        XCTAssertEqual(
            VideoDataPixelFormatPolicy.preferredPixelFormat(available: available, hdrEnabled: false),
            available[0]
        )
    }

    func testEmptyFormatListFallsBackToBGRA() {
        XCTAssertEqual(
            VideoDataPixelFormatPolicy.preferredPixelFormat(available: [], hdrEnabled: true),
            kCVPixelFormatType_32BGRA
        )
    }
}
