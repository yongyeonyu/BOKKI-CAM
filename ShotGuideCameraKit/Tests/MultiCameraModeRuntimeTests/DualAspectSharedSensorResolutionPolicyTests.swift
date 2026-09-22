import MultiCameraModeRuntime
import XCTest

final class DualAspectSharedSensorResolutionPolicyTests: XCTestCase {
    func testManualRequestsPreferFrameRateCapableCropCandidate() {
        let selected = DualAspectSharedSensorResolutionPolicy.selectSourceResolution(
            candidates: [
                candidate(
                    source: .init(width: 3_840, height: 2_160),
                    verticalCrop: .init(width: 1_216, height: 2_160),
                    horizontalCrop: .init(width: 3_840, height: 2_160),
                    frameRate: 24
                ),
                candidate(
                    source: .init(width: 4_032, height: 3_024),
                    verticalCrop: .init(width: 1_512, height: 2_688),
                    horizontalCrop: .init(width: 4_032, height: 3_024),
                    frameRate: 60
                )
            ],
            requestedVerticalResolution: .hd1080,
            requestedHorizontalResolution: .hd1080,
            verticalFrameRate: 30,
            horizontalFrameRate: 24
        )

        XCTAssertEqual(selected, MultiCameraCaptureResolution(width: 4_032, height: 3_024))
    }

    func testManualRequestsFallBackToSmallestCropCandidateWhenFrameRateIsUnavailable() {
        let selected = DualAspectSharedSensorResolutionPolicy.selectSourceResolution(
            candidates: [
                candidate(source: .uhd4K, verticalCrop: .init(width: 1_216, height: 2_160),
                          horizontalCrop: .uhd4K, frameRate: 24),
                candidate(source: .init(width: 4_032, height: 3_024),
                          verticalCrop: .init(width: 1_512, height: 2_688),
                          horizontalCrop: .init(width: 4_032, height: 3_024), frameRate: 25)
            ],
            requestedVerticalResolution: .hd1080,
            requestedHorizontalResolution: .hd1080,
            verticalFrameRate: 30,
            horizontalFrameRate: 30
        )

        XCTAssertEqual(selected, .uhd4K)
    }

    func testAutomaticRequestsPreferLargestRasterThenHigherFrameRate() {
        let selected = DualAspectSharedSensorResolutionPolicy.selectSourceResolution(
            candidates: [
                candidate(source: .uhd4K, verticalCrop: .automatic, horizontalCrop: .automatic, frameRate: 240),
                candidate(source: .init(width: 4_032, height: 3_024),
                          verticalCrop: .automatic, horizontalCrop: .automatic, frameRate: 30),
                candidate(source: .init(width: 3_024, height: 4_032),
                          verticalCrop: .automatic, horizontalCrop: .automatic, frameRate: 60)
            ],
            requestedVerticalResolution: .automatic,
            requestedHorizontalResolution: .automatic,
            verticalFrameRate: 120,
            horizontalFrameRate: 120
        )

        XCTAssertEqual(selected, MultiCameraCaptureResolution(width: 3_024, height: 4_032))
    }

    func testUnmetManualCropFallsBackToLargestAvailableRaster() {
        let selected = DualAspectSharedSensorResolutionPolicy.selectSourceResolution(
            candidates: [
                candidate(source: .uhd4K, verticalCrop: .hd720, horizontalCrop: .hd720, frameRate: 60),
                candidate(source: .init(width: 4_032, height: 3_024),
                          verticalCrop: .hd720, horizontalCrop: .hd720, frameRate: 30)
            ],
            requestedVerticalResolution: .init(width: 2_160, height: 3_840),
            requestedHorizontalResolution: .uhd4K,
            verticalFrameRate: 30,
            horizontalFrameRate: 30
        )

        XCTAssertEqual(selected, MultiCameraCaptureResolution(width: 4_032, height: 3_024))
    }

    func testEmptyInventoryReturnsAutomaticResolution() {
        XCTAssertEqual(
            DualAspectSharedSensorResolutionPolicy.selectSourceResolution(
                candidates: [],
                requestedVerticalResolution: .hd1080,
                requestedHorizontalResolution: .hd1080,
                verticalFrameRate: 30,
                horizontalFrameRate: 30
            ),
            .automatic
        )
    }

    private func candidate(
        source: MultiCameraCaptureResolution,
        verticalCrop: MultiCameraCaptureResolution,
        horizontalCrop: MultiCameraCaptureResolution,
        frameRate: Double
    ) -> DualAspectSharedSensorCandidate {
        DualAspectSharedSensorCandidate(
            sourceResolution: source,
            verticalCropResolution: verticalCrop,
            horizontalCropResolution: horizontalCrop,
            maximumFrameRate: frameRate
        )
    }
}
