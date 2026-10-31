import CoreImage
import XCTest
import Vision
@testable import CameraMediaProcessing

final class CameraPersonMaskRendererTests: XCTestCase {
    func testInvalidVisionRastersAreRejectedBeforePerformingRequest() throws {
        for source in [CIImage(color: .white), CIImage.empty()] {
            XCTAssertNil(try CameraPersonMaskRenderer.backgroundMask(for: source, quality: .fast))
        }
    }

    func testSubpixelAnalysisLimitDoesNotSubmitZeroDimensionRaster() throws {
        let source = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480))
        XCTAssertNil(try CameraPersonMaskRenderer.backgroundMask(
            for: source, quality: .fast, maximumDimension: 0.5
        ))
    }
    func testAnalysisImageDownscalesToMaximumDimensionWithoutUpscaling() {
        let source = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 4032, height: 3024))

        let analysis = CameraPersonMaskRenderer.analysisImage(source, maximumDimension: 1024)

        XCTAssertEqual(analysis.extent.width, 1024, accuracy: 0.01)
        XCTAssertEqual(analysis.extent.height, 768, accuracy: 0.01)
        XCTAssertEqual(
            CameraPersonMaskRenderer.analysisImage(analysis, maximumDimension: 2048).extent,
            analysis.extent
        )
    }

    func testAnalysisImageLeavesSourceAtOriginalSizeWhenLimitIsDisabled() {
        let source = CIImage(color: .white).cropped(to: CGRect(x: 10, y: 20, width: 640, height: 480))

        let analysis = CameraPersonMaskRenderer.analysisImage(source, maximumDimension: 0)

        XCTAssertEqual(analysis.extent, source.extent)
    }

    func testAnalysisImagePreservesAspectRatioAtMaximumDimension() {
        let source = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 1_920, height: 1_080))

        let analysis = CameraPersonMaskRenderer.analysisImage(source, maximumDimension: 512)

        XCTAssertEqual(max(analysis.extent.width, analysis.extent.height), 512, accuracy: 0.001)
        XCTAssertEqual(analysis.extent.width / analysis.extent.height, 16.0 / 9.0, accuracy: 0.001)
    }

    // HWPATH-H6: one session reuses one request per configuration; sessions never share one.
    func testSegmentationSessionReusesItsRequestPerConfiguration() {
        let session = CameraPersonSegmentationSession()
        let fast = session.slot(quality: .fast, usesCPUOnly: false)
        XCTAssertTrue(fast === session.slot(quality: .fast, usesCPUOnly: false))
        XCTAssertFalse(fast === session.slot(quality: .fast, usesCPUOnly: true))
        XCTAssertFalse(fast === session.slot(quality: .balanced, usesCPUOnly: false))
        XCTAssertFalse(fast === CameraPersonSegmentationSession().slot(quality: .fast, usesCPUOnly: false))
        XCTAssertEqual(fast.request.qualityLevel, .fast)
        XCTAssertEqual(fast.request.outputPixelFormat, kCVPixelFormatType_OneComponent8)
    }
}
