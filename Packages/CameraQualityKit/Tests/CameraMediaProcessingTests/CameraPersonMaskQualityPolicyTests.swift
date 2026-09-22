import XCTest
import Vision
import CameraMediaProcessing

final class CameraPersonMaskQualityPolicyTests: XCTestCase {
    func testStillPhotoUsesAccurateSegmentation() {
        XCTAssertEqual(
            CameraPersonMaskQualityPolicy.quality(for: .stillPhoto),
            VNGeneratePersonSegmentationRequest.QualityLevel.accurate
        )
    }

    func testLivePreviewUsesFastSegmentation() {
        XCTAssertEqual(
            CameraPersonMaskQualityPolicy.quality(for: .livePreview),
            VNGeneratePersonSegmentationRequest.QualityLevel.fast
        )
    }

    func testVideoFrameUsesFastSegmentation() {
        XCTAssertEqual(
            CameraPersonMaskQualityPolicy.quality(for: .videoFrame),
            VNGeneratePersonSegmentationRequest.QualityLevel.fast
        )
    }
}
